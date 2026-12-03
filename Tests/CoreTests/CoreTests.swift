import XCTest
@testable import Core

final class CoreTests: XCTestCase {
    func testPricing() {
        let million = Tokens(input: 1_000_000, output: 1_000_000, cacheRead: 1_000_000, write5m: 1_000_000, write1h: 1_000_000)
        XCTAssertEqual(Pricing.cost(model: "claude-opus-5-5", tokens: million)!, 4 + 20 + 0.2 + 5 + 8, accuracy: 1e-9)
        XCTAssertEqual(Pricing.cost(model: "claude-opus-5-5", tokens: million, fast: true)!, 2 * 37.2, accuracy: 1e-9)
        XCTAssertEqual(Pricing.cost(model: "claude-haiku-4-5-20251001", tokens: Tokens(input: 1_000_000))!, 1, accuracy: 1e-9)
        XCTAssertNil(Pricing.cost(model: "claude-opus-5-9", tokens: million))
        XCTAssertEqual(Pricing.displayName("claude-sonnet-5-5"), "Sonnet 5.5")
    }

    func testParseDedupeAdvisorAndPartialLine() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("s.jsonl")
        let head = #""sessionId":"s","cwd":"/a/my-project","isSidechain":false"#
        let user = #"{"type":"user",\#(head),"uuid":"u1","timestamp":"2026-11-01T10:00:00.000Z","message":{"content":"hello"}}"#
        func assistant(_ output: Int) -> String {
            #"{"type":"assistant",\#(head),"requestId":"r","timestamp":"2026-11-01T10:00:05.000Z","message":{"id":"m","model":"claude-opus-5-5","usage":{"input_tokens":10,"output_tokens":\#(output),"iterations":[{"type":"advisor_message","model":"claude-opus-5-5","input_tokens":5,"output_tokens":5}]}}}"#
        }
        let tool = #"{"type":"user",\#(head),"timestamp":"2026-11-01T10:00:06.000Z","message":{"content":[{"type":"tool_result","content":"x"}]}}"#
        let second = assistant(100)
        try Data("\(user)\n\(assistant(1))\n\(tool)\n\(second.prefix(40))".utf8).write(to: url)
        var data = FileData()
        try TranscriptParser.read(url, into: &data)
        XCTAssertEqual(data.prompts.map(\.text), ["hello"])
        XCTAssertEqual(data.replies.map(\.tokens.output), [1, 5])

        try Data("\(user)\n\(assistant(1))\n\(tool)\n\(second)\n".utf8).write(to: url)
        try TranscriptParser.read(url, into: &data)
        XCTAssertEqual(data.replies.map(\.tokens.output), [100, 5], "same response counted once, largest usage wins")

        // The same history copied into a resumed session must not be billed twice.
        var copy = data
        copy.sessionID = "resumed"
        let snapshot = Snapshot(files: ["a.jsonl": data, "b.jsonl": copy])
        XCTAssertEqual(snapshot.sessions.count, 1)
        XCTAssertEqual(snapshot.sessions[0].messages.count, 1)
        XCTAssertEqual(snapshot.projects[0].name, "my-project")
        let microDollars: Double = 2160 // 10*4 + 100*20 + advisor 5*4 + 5*20
        XCTAssertEqual(snapshot.totalCost, microDollars / 1_000_000, accuracy: 1e-12)
    }

    func testUnsplitCacheWritesAreOneHour() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).jsonl")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data((#"{"type":"assistant","sessionId":"s","timestamp":"2026-11-01T10:00:00Z","message":{"id":"m","model":"claude-opus-5","usage":{"cache_creation_input_tokens":100,"cache_creation":{"ephemeral_5m_input_tokens":10,"ephemeral_1h_input_tokens":20}}}}"# + "\n").utf8).write(to: url)
        var data = FileData()
        try TranscriptParser.read(url, into: &data)
        XCTAssertEqual(data.replies[0].tokens, Tokens(write5m: 10, write1h: 90))
    }

    func testSkillsAndConnectors() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).jsonl")
        defer { try? FileManager.default.removeItem(at: url) }
        let id = "11111111-2222-3333-4444-555555555555"
        func attachment(_ body: String) -> String {
            #"{"parentUuid":"p","isSidechain":false,"attachment":{\#(body)},"type":"attachment","sessionId":"s","cwd":"/p"}"#
        }
        let lines = [
            attachment(#""type":"skill_listing","content":"- a:one: first line\nTRIGGER - not a skill\n- two\n- three: third","names":["a:one","two","three"]"#),
            attachment(#""type":"deferred_tools_delta","addedNames":["Read","mcp__\#(id)__run","mcp__plugin_d_x__q","mcp__claude_ai_Supabase__q"],"needsAuthMcpServers":["plugin:d:y"],"failedMcpServers":[{"name":"plugin:d:z","error":"secret"}]"#),
            #"{"type":"assistant","sessionId":"s","timestamp":"2026-11-01T10:00:00Z","attributionSkill":"a:one","attributionMcpServer":"\#(id)","message":{"id":"m","model":"claude-opus-5","usage":{"output_tokens":1}}}"#,
        ]
        try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: url)
        var data = FileData()
        try TranscriptParser.read(url, into: &data)
        XCTAssertEqual(data.toolbox.skills, ["a:one", "two", "three"])
        XCTAssertEqual(data.descriptions, ["a:one": "first line\nTRIGGER - not a skill", "three": "third"])
        var installed = Installed()
        installed.connectors = ["s": [id: "Supabase"]]
        let box = Snapshot(files: ["s.jsonl": data], installed: installed).toolbox(project: "/p")
        XCTAssertEqual(box.usedSkills, ["a:one"])
        XCTAssertEqual(box.servers["claude_ai_Supabase"], Server(name: "claude.ai Supabase", status: .available, used: true), "uuid and tool-prefix spellings are one connector")
        XCTAssertEqual(box.servers["claude_ai_Supabase"]?.kind, .claudeAI)
        XCTAssertEqual(box.servers.count, 4)
        XCTAssertEqual(box.servers["plugin_d_y"]?.status, .needsAuth)
        XCTAssertEqual(box.servers["plugin_d_z"]?.status, .failed)
        XCTAssertEqual(box.servers["plugin_d_x"]?.kind, .plugin)
        XCTAssertEqual(Installed.frontmatterDescription("---\nname: x\ndescription: >\n  folded\n  text\n---\nbody"), "folded text")
    }

    func testContextSizes() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).jsonl")
        defer { try? FileManager.default.removeItem(at: url) }
        func attachment(_ body: String) -> String {
            #"{"parentUuid":"p","isSidechain":false,"attachment":{\#(body)},"type":"attachment","sessionId":"s"}"#
        }
        let lines = [
            attachment(#""type":"instructions","files":[{"path":"/a/CLAUDE.md","content":"12345"}]"#),
            attachment(#""type":"prompt_snapshot","systemPrompt":["ab","cde"]"#),
            attachment(#""type":"agent_listing_delta","addedTypes":["x"],"addedLines":["1234"]"#),
            attachment(#""type":"mcp_instructions_delta","addedNames":["srv"],"addedBlocks":["123"]"#),
            attachment(#""type":"skill_listing","content":"- a: bc","names":["a"]"#),
            attachment(#""type":"skill_listing","content":"- a: bc","names":["a"]"#),
            #"{"type":"api-request-shape","sessionId":"s","shape":{"tools":[{"name":"T","description":"tool_result"}]}}"#,
        ]
        try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: url)
        var data = FileData()
        try TranscriptParser.read(url, into: &data)
        XCTAssertEqual(data.context?["Instruction and memory files"], ["/a/CLAUDE.md": 5])
        XCTAssertEqual(data.context?["System prompt"], ["System prompt": 5])
        XCTAssertEqual(data.context?["Agents"], ["x": 4])
        XCTAssertEqual(data.context?["Connector instructions"], ["srv": 3])
        XCTAssertEqual(data.context?["Skill list"], ["a": 7], "a repeated listing is not counted twice")
        XCTAssertEqual(data.context?["Tool definitions"]?["T"], #"{"name":"T","description":"tool_result"}"#.count)
    }

    func testFullTextSearch() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).jsonl")
        defer { try? FileManager.default.removeItem(at: url) }
        let lines = [
            #"{"type":"user","sessionId":"s","message":{"content":[{"type":"tool_result","content":"needle in output"}]}}"#,
            #"{"type":"user","sessionId":"s","message":{"content":"<system-reminder>needle</system-reminder>"}}"#,
            #"{"type":"assistant","sessionId":"s","message":{"content":[{"type":"text","text":"found the Needle\nhere"}]}}"#,
        ]
        try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: url)
        XCTAssertEqual(TranscriptParser.search(url, for: "needle")?.session, "s")
        XCTAssertEqual(TranscriptParser.search(url, for: "needle")?.snippet, "found the Needle here")
        XCTAssertNil(TranscriptParser.search(url, for: "output"))
    }

    func testSessionState() {
        let end = Date(timeIntervalSince1970: 1_000_000)
        var session = Session(id: "s", title: "t", project: "p", start: end, end: end, cost: 0, context: 0, cacheExpires: nil,
                              waitingSince: nil, costByModel: [:], messages: [], toolbox: Toolbox())
        XCTAssertEqual(session.state(now: end + 60), .working)
        XCTAssertEqual(session.state(now: end + 700), .idle)
        XCTAssertNil(session.state(now: end + 4000))
        session.waitingSince = end
        XCTAssertEqual(session.state(now: end + 700), .waiting)
    }

    func testPluginEditKeepsEverythingElse() throws {
        func edit(_ text: String, _ id: String, _ on: Bool) throws -> String {
            String(decoding: try PluginSettings.edited(Data(text.utf8), id: id, enabled: on), as: UTF8.self)
        }
        let file = """
        {
          "env": {"enabledPlugins": {"a@m": true}, "note": "} \\" {"},
          "enabledPlugins": {
            "a@m": true,
            "b@m": false
          },
          "n": 0.1
        }
        """
        let nested = #""enabledPlugins": {"a@m": true}, "note""#
        XCTAssertEqual(try edit(file, "a@m", false), file.replacingOccurrences(of: "    \"a@m\": true", with: "    \"a@m\": false"))
        XCTAssertTrue(try edit(file, "a@m", false).contains(nested), "only the top-level block is edited")
        XCTAssertEqual(try edit(file, "c@synced", false),
                       file.replacingOccurrences(of: "\"enabledPlugins\": {\n", with: "\"enabledPlugins\": {\n    \"c@synced\": false,\n"))
        XCTAssertEqual(try edit("{}", "a@m", true), "{\n  \"enabledPlugins\": {\n    \"a@m\": true\n  }\n}")
        XCTAssertEqual(try edit("{\"enabledPlugins\": { }}", "a@m", true), "{\"enabledPlugins\": {\n    \"a@m\": true\n  }}")
        XCTAssertNoThrow(try edit("{\"x\": [1, {\"y\": null}]}", "a/b@m", false))
        for bad in ["", "[]", "{ // comment\n}", "{\"enabledPlugins\": []}", "{\"enabledPlugins\": {}, \"enabledPlugins\": 0}"] {
            XCTAssertThrowsError(try edit(bad, "a@m", true), bad)
        }
    }

    func testPluginSwitchBackupAndUndo() throws {
        let config = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let backups = config.appendingPathComponent("backups")
        try FileManager.default.createDirectory(at: config, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: config) }
        let real = config.appendingPathComponent("real.json"), link = config.appendingPathComponent("settings.json")
        let original = Data("{\"enabledPlugins\": {\"a@m\": true}}".utf8)
        try original.write(to: real)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: real.path)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)

        let change = try XCTUnwrap(PluginSettings.set("a@m", enabled: false, was: true, config: config, backups: backups))
        XCTAssertNil(try PluginSettings.set("a@m", enabled: false, was: true, config: config, backups: backups))
        XCTAssertEqual(try String(contentsOf: real, encoding: .utf8), "{\"enabledPlugins\": {\"a@m\": false}}")
        XCTAssertNoThrow(try FileManager.default.destinationOfSymbolicLink(atPath: link.path))
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: real.path)[.posixPermissions] as? Int, 0o600)
        let saved = try FileManager.default.contentsOfDirectory(atPath: backups.path)
        XCTAssertEqual(try Data(contentsOf: backups.appendingPathComponent(saved[0])), original)
        try PluginSettings.undo(change, config: config, backups: backups)
        XCTAssertEqual(try Data(contentsOf: real), original)

        // Someone else wrote in between: undo flips only its own value.
        let second = try XCTUnwrap(PluginSettings.set("a@m", enabled: false, was: true, config: config, backups: backups))
        try Data("{\"enabledPlugins\": {\"a@m\": false}, \"new\": 1}".utf8).write(to: real)
        try PluginSettings.undo(second, config: config, backups: backups)
        XCTAssertEqual(try String(contentsOf: real, encoding: .utf8), "{\"enabledPlugins\": {\"a@m\": true}, \"new\": 1}")
    }

    func testPluginSwitchRefusesBrokenLinkAndLockedPlugins() throws {
        let config = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: config.appendingPathComponent("plugins"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: config) }
        let link = config.appendingPathComponent("settings.json")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: config.appendingPathComponent("gone.json"))
        XCTAssertThrowsError(try PluginSettings.set("a@m", enabled: true, was: false, config: config, backups: config))
        XCTAssertNoThrow(try FileManager.default.destinationOfSymbolicLink(atPath: link.path))

        try FileManager.default.removeItem(at: link)
        try Data(#"{"enabledPlugins":{"off@m":false,"on@m":true,"odd@m":null}}"#.utf8).write(to: link)
        try Data(#"{"plugins":{"off@m":[{"scope":"local"}],"on@m":[{"scope":"local"}]}}"#.utf8)
            .write(to: config.appendingPathComponent("plugins/installed_plugins.json"))
        let managed = Installed(config: config).managed
        XCTAssertEqual(managed.map(\.enabled), [false, true])
        XCTAssertEqual(managed.map { $0.locked == nil }, [false, true], "a project plugin can be switched off, not on everywhere")
    }

    func testLiveLimits() throws {
        let now = Date(timeIntervalSince1970: 1_000_000)
        var info = AccountInfo()
        info.apply(usage: ["five_hour": ["utilization": 0.0, "resets_at": NSNull()],
                           "seven_day": ["utilization": 12.0, "resets_at": "1970-01-20T00:00:00Z"]], fetched: now)
        XCTAssertEqual(Limits.fiveHour(info, snapshot: Snapshot(), now: now), LimitWindow(percent: 0, resets: nil, estimated: false))
        XCTAssertEqual(Limits.week(info, snapshot: Snapshot(), now: now).percent, 12)
        XCTAssertNil(Limits.fiveHour(info, snapshot: Snapshot(), now: now + 3600).percent, "an old 'no window' answer expires")
        info.apply(usage: [:], fetched: now + 1)
        info.apply(usage: ["seven_day": ["utilization": 99.0, "resets_at": "1970-01-20T00:00:00Z"]], fetched: now - 1)
        XCTAssertEqual(info.week?.percent, 12, "empty or older answers change nothing")
    }

    func testUsageAnswer() async throws {
        let now = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-11-30T07:00:00Z"))
        func at(_ text: String) -> Date? { ISO8601DateFormatter().date(from: text) }
        func answer(_ result: String, turns: Int = 0) -> Data {
            try! JSONSerialization.data(withJSONObject: ["num_turns": turns, "result": result])
        }
        let real = "You are currently using your subscription\n\nCurrent session: 31% used · resets Nov 30 at 11am (Europe/Warsaw)\nCurrent week (all models): 13% used · resets Dec 6 at 3pm (Europe/Warsaw)\n"
        let reading = try LiveLimits.parse(answer(real), now: now)
        XCTAssertEqual(reading.fiveHour?.percent, 31)
        XCTAssertEqual(reading.fiveHour?.resets, at("2026-11-30T10:00:00Z"))
        XCTAssertEqual(reading.week?.resets, at("2026-12-06T14:00:00Z"))
        XCTAssertEqual(LiveLimits.date("4:10pm", zone: "Europe/Warsaw", now: now), at("2026-11-30T15:10:00Z"))
        XCTAssertEqual(LiveLimits.date("1am", zone: "UTC", now: now), at("2026-12-01T01:00:00Z"), "tomorrow")
        XCTAssertEqual(LiveLimits.date("Jan 2 at 9:30am", zone: "UTC", now: at("2026-12-30T00:00:00Z")!), at("2027-01-02T09:30:00Z"))
        let idle = try LiveLimits.parse(answer("Current session: 0% used\nCurrent week (all models): 5% used · resets someday"), now: now)
        XCTAssertEqual(idle.fiveHour?.percent, 0)
        XCTAssertNil(idle.week, "a reset that cannot be read is not taken as no window")
        XCTAssertThrowsError(try LiveLimits.parse(answer("Not signed in"), now: now))
        XCTAssertThrowsError(try LiveLimits.parse(answer(real, turns: 1), now: now)) { XCTAssertEqual($0 as? LiveLimits.Failure, .spent) }

        // A stand-in for the real tool.
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let tool = dir.appendingPathComponent("claude")
        try Data("#!/bin/sh\n[ \"$2\" = /usage ] || exit 1\necho '{\"num_turns\":0,\"result\":\"Current session: 0% used\"}'\n".utf8).write(to: tool)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: tool.path)
        let fetched = try await LiveLimits.fetch(tool: tool, folder: dir.appendingPathComponent("run"))
        XCTAssertEqual(fetched.fiveHour?.percent, 0)

        let stubborn = Process()   // ignores the polite request to stop
        stubborn.executableURL = URL(fileURLWithPath: "/bin/sh")
        stubborn.arguments = ["-c", "trap '' TERM; exec sleep 30"]
        let started = Date()
        try await stubborn.finish(within: 1)
        XCTAssertLessThan(Date().timeIntervalSince(started), 15)
    }

    /// Opt-in, runs the real tool, which uses none of the limit. Run: CCH_LIVE=1 swift test --filter testFetchLive
    func testFetchLive() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["CCH_LIVE"] == "1")
        let tool = try XCTUnwrap(Resume.tool())
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("cch-usage-test")
        let reading = try await LiveLimits.fetch(tool: tool, folder: folder)
        print("LIVE five", String(describing: reading.fiveHour), "| week", String(describing: reading.week))
        XCTAssertNotNil(reading.week)
    }

    func testPromptText() {
        XCTAssertNil(TranscriptParser.promptText("<task-notification>x"))
        XCTAssertEqual(TranscriptParser.promptText("<command-message>a</command-message><command-name>/clear</command-name>"), "/clear")
        XCTAssertEqual(TranscriptParser.promptText([["type": "text", "text": "<system-reminder>"], ["type": "text", "text": "fix it"]]), "fix it")
    }

    func testLimits() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        let h = 3600.0
        // 12h ago opens a window, 6h ago opens the next, 1h ago a third that is still running.
        XCTAssertEqual(Limits.estimatedReset(activity: [now - 12 * h, now - 6 * h, now - 4 * h, now - h], now: now), now + 4 * h)
        XCTAssertNil(Limits.estimatedReset(activity: [now - 6 * h], now: now))

        var info = AccountInfo(json: Data(#"{"oauthAccount":{"organizationType":"claude_pro"},"cachedUsageUtilization":{"fetchedAtMs":1000,"utilization":{"five_hour":{"utilization":52,"resets_at":"1970-01-02T00:00:00.5+00:00"},"seven_day":{"utilization":37,"resets_at":"1970-01-03T00:00:00+00:00"}}}}"#.utf8))
        XCTAssertEqual(info.planPrice, 20)
        XCTAssertNil(Limits.fiveHour(info, snapshot: Snapshot(), now: now).percent, "expired cache must not be shown as current")
        XCTAssertEqual(Limits.week(info, snapshot: Snapshot(), now: now).resets, Date(timeIntervalSince1970: 2 * 86400 + 2 * Limits.weekLength))
        info.week = (37, now + h)
        XCTAssertEqual(Limits.week(info, snapshot: Snapshot(), now: now).percent, 37)
    }

    /// Opt-in check of our prices against the totals Claude Code recorded itself.
    /// Run: CCH_REAL=1 swift test --filter testAgainstRecordedCosts
    func testAgainstRecordedCosts() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["CCH_REAL"] == "1")
        let root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/projects")
        var recorded: [String: [String: Any]] = [:]
        let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)
        while let url = walker?.nextObject() as? URL {
            guard url.pathExtension == "jsonl" else { continue }
            for line in try String(decoding: Data(contentsOf: url), as: UTF8.self).split(separator: "\n") where line.hasPrefix(#"{"type":"cost-state""#) {
                if let j = try JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any], let id = j["sessionId"] as? String { recorded[id] = j }
            }
        }
        // Per model: price Claude Code's own token counts with our table. This isolates the price table from log coverage.
        var theirs: [String: Double] = [:], ours: [String: Double] = [:]
        for state in recorded.values {
            for (model, value) in state["modelUsage"] as? [String: [String: Any]] ?? [:] {
                func n(_ k: String) -> Int { value[k] as? Int ?? 0 }
                var t = Tokens(input: n("inputTokens"), output: n("outputTokens"), cacheRead: n("cacheReadInputTokens"),
                               write5m: n("cacheCreationEphemeral5mInputTokens"), write1h: n("cacheCreationEphemeral1hInputTokens"),
                               webSearches: n("webSearchRequests"))
                // The recorded 5m/1h split is often partial; Claude Code priced the remainder at the 1-hour rate.
                t.write1h += max(0, n("cacheCreationInputTokens") - t.write5m - t.write1h)
                guard let cost = Pricing.cost(model: model, tokens: t), !model.contains("haiku-5-5") else { continue }
                theirs[model, default: 0] += value["costUSD"] as? Double ?? 0
                ours[model, default: 0] += cost
            }
        }
        for (model, value) in theirs.sorted(by: { $0.key < $1.key }) {
            print(String(format: "PRICE %@ recorded %.2f ours %.2f", model, value, ours[model]!))
        }
    }

    func testScanRealLogs() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["CCH_REAL"] == "1")
        let root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/projects")
        let start = Date()
        let home = FileManager.default.homeDirectoryForCurrentUser
        let result = await TranscriptStore(root: root, cacheURL: nil, configURL: home.appendingPathComponent(".claude"),
                                           desktopURL: home.appendingPathComponent("Library/Application Support/Claude/claude-code-sessions")).refresh(force: true)
        let s = try XCTUnwrap(result)
        if let o = s.sessions.first(where: { $0.id == ProcessInfo.processInfo.environment["CCH_SESSION"] }) { print("ONE", o.cost, o.messages.count, o.start, o.end) }
        let asked = Date()
        let stats = s.statistics()
        XCTAssertEqual(stats.cost, s.totalCost, accuracy: 1e-6)
        let latest = s.statistics(session: s.sessions[0].id)
        XCTAssertEqual(latest.cost, s.sessions[0].cost, accuracy: 1e-6)
        print(String(format: "STATS %.3fs windows %d files %d missing %d one $%.2f", Date().timeIntervalSince(asked), stats.windows.count,
                     stats.files.count, stats.missingCalls, latest.cost), stats.usage.map { "\($0.title) \($0.used.count)/\($0.available)" })
        let box = s.toolbox(project: nil)
        print("TOOLS skills", box.skills.count, "described", box.skills.filter { s.installed.descriptions[$0] != nil }.count, "used", box.usedSkills.count,
              "plugins", s.installed.plugins.count, "servers", box.servers.values.map { "\($0.name) [\($0.status)\($0.used ? ", used" : "")]" }.sorted())
        print(String(format: "SCAN %.1fs sessions %d projects %d replies %d total $%.2f", Date().timeIntervalSince(start),
                     s.sessions.count, s.projects.count, s.timeline.count, s.totalCost), "unpriced", s.unpricedModels)
    }

    func testAlerts() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let reply = Reply(key: "k", date: now - 60, model: "claude-opus-5-5",
                          tokens: Tokens(input: 10, cacheRead: 160_000, write1h: 1_000_000), fast: false, sidechain: false)
        var file = FileData()
        (file.sessionID, file.replies) = ("s", [reply])
        let snapshot = Snapshot(files: ["s.jsonl": file])
        XCTAssertEqual(snapshot.sessions[0].cacheExpires, reply.date + 3600)

        let low = LimitWindow(percent: 85, resets: now + 600, estimated: false)
        let unknown = LimitWindow(percent: nil, resets: now + 600, estimated: true)
        let on = Alerts.Switches(session: true, cache: true, limits: true, waiting: false, sessionCost: 5, sessionContext: 150_000)
        let alerts = Alerts.due(snapshot, fiveHour: low, week: unknown, switches: on, now: now)
        XCTAssertEqual(alerts.map { $0.id.prefix { $0 != "-" } }, ["cost", "context", "cache", "low", "renewed"])
        XCTAssertEqual(alerts[2].at, reply.date + 3300)
        XCTAssertEqual(alerts[4].at, now + 600)

        let off = Alerts.Switches(session: false, cache: false, limits: false, waiting: false, sessionCost: 5, sessionContext: 150_000)
        XCTAssertEqual(Alerts.due(snapshot, fiveHour: low, week: low, switches: off, now: now), [])
        XCTAssertEqual(Alerts.due(snapshot, fiveHour: unknown, week: unknown, switches: on, now: now + 7200), [], "idle sessions stay quiet")
    }

    func testTips() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let reply = Reply(key: "k", date: now - 3400, model: "claude-opus-5-5",
                          tokens: Tokens(input: 10, cacheRead: 160_000, write1h: 1_000_000), fast: false, sidechain: false)
        var file = FileData()
        (file.sessionID, file.replies) = ("s", [reply])
        let snapshot = Snapshot(files: ["s.jsonl": file])
        let low = LimitWindow(percent: 85, resets: now + 600, estimated: false)
        let unknown = LimitWindow(percent: nil, resets: nil, estimated: true)
        let tips = Tips.now(snapshot, fiveHour: low, week: unknown, now: now)
        XCTAssertEqual(tips.count, 2)
        XCTAssertTrue(tips[0].contains("prompt cache") && tips[1].contains("5-hour limit is 85%"))
        XCTAssertEqual(Tips.now(snapshot, fiveHour: low, week: low, now: now, limit: 1).count, 1)
        XCTAssertEqual(Tips.now(snapshot, fiveHour: unknown, week: unknown, now: now - 3000), [], "cache has plenty of time left")
    }

    func testWaitingForTheUser() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).jsonl")
        defer { try? FileManager.default.removeItem(at: url) }
        let head = #""sessionId":"s","isSidechain":false"#
        func assistant(_ block: String, _ stop: String) -> String {
            #"{"type":"assistant",\#(head),"timestamp":"2026-11-01T10:00:00Z","message":{"id":"m","model":"claude-opus-5-5","stop_reason":"\#(stop)","content":[\#(block)],"usage":{"input_tokens":1}}}"#
        }
        var data = FileData()
        func read(_ line: String) throws -> Date? {
            try Data("\(line)\n".utf8).write(to: url)
            data.offset = 0
            try TranscriptParser.read(url, into: &data)
            return data.waitingSince
        }
        XCTAssertNotNil(try read(assistant(#"{"type":"text","text":"done"}"#, "end_turn")))
        XCTAssertNil(try read(#"{"type":"user",\#(head),"timestamp":"2026-11-01T10:01:00Z","message":{"content":"next"}}"#))
        XCTAssertNotNil(try read(assistant(#"{"type":"tool_use","name":"AskUserQuestion"}"#, "tool_use")))
        XCTAssertNil(try read(#"{"type":"user",\#(head),"message":{"content":[{"type":"tool_result","content":"a"}]}}"#))
        XCTAssertNil(try read(assistant(#"{"type":"tool_use","name":"Bash"}"#, "tool_use")))
        XCTAssertEqual(Snapshot(files: ["s.jsonl": data]).sessions.first?.runningTool, "Bash")
        _ = try read(#"{"type":"user",\#(head),"message":{"content":[{"type":"tool_result","content":"a"}]}}"#)
        XCTAssertNil(data.runningTool)

        let since = try XCTUnwrap(try read(assistant(#"{"type":"text","text":"done"}"#, "end_turn")))
        let on = Alerts.Switches(session: false, cache: false, limits: false, waiting: true, sessionCost: 5, sessionContext: 150_000, ready: true)
        let unknown = LimitWindow(percent: nil, resets: nil, estimated: true)
        func titles(_ now: Date) -> [String] {
            Alerts.due(Snapshot(files: ["s.jsonl": data]), fiveHour: unknown, week: unknown, switches: on, now: now).map(\.title)
        }
        // A finished answer is announced at once, and not when it is old news; never as "waiting".
        XCTAssertEqual(titles(since + 5), ["Answer is ready"])
        XCTAssertEqual(titles(since + 400), [])
        // A question waits 2 minutes.
        let asked = try XCTUnwrap(try read(assistant(#"{"type":"tool_use","name":"AskUserQuestion"}"#, "tool_use")))
        XCTAssertEqual(titles(asked + 60), [])
        XCTAssertEqual(titles(asked + 180), ["Session is waiting for you"])
    }

    func testForecast() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func full(_ percent: Double, left: TimeInterval) -> Date? {
            Limits.fullAt(LimitWindow(percent: percent, resets: now + left, estimated: false), length: Limits.session, now: now)
        }
        XCTAssertEqual(full(50, left: 4 * 3600), now + 3600, "half used in one hour")
        XCTAssertNil(full(10, left: 4 * 3600), "resets first")
        XCTAssertNil(full(20, left: Limits.session - 60), "too early")
    }

    func testPace() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func gone(_ percent: Double?, left: TimeInterval, estimated: Bool = false) -> Double? {
            Limits.pace(LimitWindow(percent: percent, resets: now + left, estimated: estimated), length: Limits.weekLength, now: now)
        }
        XCTAssertEqual(try XCTUnwrap(gone(40, left: 4 * 86400)), 3.0 / 7, accuracy: 1e-9)
        XCTAssertNil(gone(nil, left: 86400), "no percent")
        XCTAssertNil(gone(60, left: 86400, estimated: true))
        XCTAssertNil(gone(60, left: 8 * 86400), "reset further away than the window")
    }

    func testDayBudget() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        func at(_ day: Int, _ hour: Int) -> Date { calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour))! }
        let sunday = at(6, 15), nextSunday = at(13, 15)   // Dec 3 is a Thursday
        func update(_ prior: DayBudget?, _ percent: Double, _ now: Date, resets: Date) -> DayBudget {
            DayBudget.update(prior, percent: percent, resets: resets, now: now, calendar: calendar)
        }
        XCTAssertEqual(Limits.daysLeft(until: sunday, now: at(3, 23), calendar: calendar), 4, "Thu, Fri, Sat, Sun")
        XCTAssertEqual(Limits.daysLeft(until: at(7, 0), now: at(3, 8), calendar: calendar), 4, "a reset at midnight does not count its own day")
        XCTAssertEqual(Limits.daysLeft(until: sunday, now: at(6, 8), calendar: calendar), 1)

        // Thursday: 40% used at the start, 15% a day. Using 30% during the day does not change it.
        var day = update(nil, 40, at(3, 6), resets: sunday)
        XCTAssertEqual(day.budget, 15)
        day = update(day, 70, at(3, 20), resets: sunday)
        XCTAssertEqual(day.budget, 15)
        let used = try XCTUnwrap(day.today(percent: 70))
        XCTAssertEqual(used.used, 30)
        XCTAssertGreaterThan(used.used, used.budget, "exceeded")
        // Friday: the start is the last percent of Thursday.
        let friday = update(day, 72, at(4, 7), resets: sunday)
        XCTAssertEqual(friday.start, 70)
        XCTAssertEqual(try XCTUnwrap(friday.budget), 10, accuracy: 1e-9, "30% left over 3 days")
        // The week renews on Sunday at 15:00: no budget that day, Monday counts from the last percent.
        let renewed = update(friday, 2, at(6, 16), resets: nextSunday)
        XCTAssertNil(renewed.budget)
        XCTAssertNil(renewed.today(percent: 2))
        let monday = update(renewed, 5, at(7, 8), resets: nextSunday)
        XCTAssertEqual(monday.start, 2)
        XCTAssertEqual(try XCTUnwrap(monday.budget), 98.0 / 7, accuracy: 1e-9)
        // After days without the app the first percent seen is the start.
        XCTAssertEqual(update(day, 80, at(5, 9), resets: sunday).start, 80)
    }

    func testWorking() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var file = FileData()
        (file.sessionID, file.replies) = ("s", [Reply(key: "k", date: now, model: "claude-opus-5-5", tokens: Tokens(input: 1), fast: false, sidechain: false)])
        XCTAssertTrue(Snapshot(files: ["s.jsonl": file]).isWorking(now: now + 60))
        XCTAssertFalse(Snapshot(files: ["s.jsonl": file]).isWorking(now: now + 700))
        file.waitingSince = now
        XCTAssertFalse(Snapshot(files: ["s.jsonl": file]).isWorking(now: now + 60))
    }

    func testUnusedPlugins() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var file = FileData()
        (file.sessionID, file.replies) = ("s", [Reply(key: "k", date: now, model: "claude-opus-5-5", tokens: Tokens(input: 1), fast: false, sidechain: false)])
        file.context = ["skills": ["big:a": 40_000, "mid:a": 20_000, "small:a": 4_000, "used:a": 40_000, "off:a": 40_000, "acct:a": 40_000]]
        file.toolbox.usedSkills = ["used:a"]
        var installed = Installed()
        func plugin(_ name: String, enabled: Bool = true, locked: String? = nil) -> ManagedPlugin {
            ManagedPlugin(id: "\(name)@m", enabled: enabled, version: "1", locked: locked)
        }
        installed.managed = [plugin("small"), plugin("mid"), plugin("big"), plugin("used"), plugin("off", enabled: false), plugin("acct", locked: "account")]
        let found = Snapshot(files: ["s.jsonl": file], installed: installed).unusedPlugins()
        XCTAssertEqual(found.map(\.name), ["big", "mid"], "biggest first; small, used, off and locked ones are left out")
        XCTAssertEqual(found.first?.tokens, 10_000)
    }

    func testStuck() throws {
        let end = Date(timeIntervalSince1970: 1_800_000_000)
        var session = Session(id: "s", title: "t", project: "/a", start: end, end: end, cost: 0, context: 0, costByModel: [:], messages: [], toolbox: Toolbox())
        XCTAssertNil(session.runningLine(now: end + 60), "no tool")
        session.runningTool = "mcp__srv__Fetch"
        XCTAssertEqual(session.runningLine(now: end + 60), "Running Fetch")
        XCTAssertNil(session.stuckFor(now: end + 299))
        XCTAssertEqual(session.stuckFor(now: end + 420), 420)
        XCTAssertTrue(try XCTUnwrap(session.runningLine(now: end + 420)).hasPrefix("Fetch: no progress for"))
        XCTAssertNotNil(session.stuckFor(now: end + 1800), "still shown after the working window")
        XCTAssertNil(session.stuckFor(now: end + 3700), "quiet for over an hour")
        session.waitingSince = end
        XCTAssertNil(session.stuckFor(now: end + 420), "waiting for an answer is not stuck")
    }

    func testSessionSearch() {
        let session = Session(id: "s", title: "Fix the build", project: "/a/helper", start: .distantPast, end: .distantPast, cost: 0, context: 0,
                              costByModel: [:], messages: [Message(id: "m", date: .distantPast, text: "add dark mode")], toolbox: Toolbox())
        for query in ["", "BUILD", "helper", "dark"] { XCTAssertTrue(session.matches(query), query) }
        XCTAssertFalse(session.matches("windows"))
    }

    func testHandoff() {
        let messages = (1...20).map { Message(id: "\($0)", date: .distantPast, text: "step \($0).") }
        let note = Session(id: "s", title: "Fix", project: "/a/b", start: .distantPast, end: .distantPast, cost: 0, context: 0,
                           costByModel: [:], messages: messages, toolbox: Toolbox()).handoff
        XCTAssertTrue(note.contains("/a/b") && note.contains("- step 20.") && note.contains("- step 6."))
        XCTAssertFalse(note.contains("- step 5."))
    }

    func testReport() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func reply(_ key: String, _ model: String, daysAgo: Double) -> Reply {
            Reply(key: key, date: now - daysAgo * 86400, model: model, tokens: Tokens(input: 1_000_000), fast: false, sidechain: false)
        }
        var file = FileData()
        (file.sessionID, file.replies) = ("s", [reply("a", "claude-opus-5-5", daysAgo: 10), reply("b", "claude-opus-5-5", daysAgo: 1),
                                                reply("c", "claude-haiku-4-5", daysAgo: 1)])
        let snapshot = Snapshot(files: ["s.jsonl": file])
        let report = snapshot.report(now: now)
        let opus = Pricing.cost(model: "claude-opus-5-5", tokens: Tokens(input: 1_000_000))!
        let sonnet = Pricing.cost(model: "claude-sonnet-5-5", tokens: Tokens(input: 1_000_000))!
        XCTAssertEqual(report.previous, opus, accuracy: 1e-9)
        XCTAssertEqual(report.cost, opus + 1, accuracy: 1e-9)
        XCTAssertEqual(report.onSonnet, min(opus, sonnet) + 1, accuracy: 1e-9, "a cheaper model is never repriced upwards")
        XCTAssertEqual(report.byModel.map(\.model), ["claude-opus-5-5", "claude-haiku-4-5"])
        XCTAssertEqual(snapshot.records().session?.id, "s")
    }

    func testSchedule() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        var work = Schedule.Day()   // work at 15:00
        work.on = true
        var schedule = Schedule()
        schedule.days = [2: work, 3: work]   // Monday, Tuesday
        XCTAssertEqual(schedule.cron, ["33 11 * * 1,2"], "reset 16:30, sent just after 11:30")
        schedule.days[3]?.windows = 2   // Tuesday only
        XCTAssertEqual(schedule.cron, ["33 11 * * 1,2", "33 16 * * 2"])
        schedule.days[2]?.windows = 2
        XCTAssertEqual(schedule.cron, ["33 11,16 * * 1,2"])
        XCTAssertEqual(schedule.collisions, [])
        schedule.days[2]?.windows = 9
        XCTAssertEqual(schedule.runs.count, 6, "Monday is capped at four, Tuesday has two")
        let old = Data(#"{"windows":3,"offset":90,"days":{"2":{"on":true,"fromStart":true,"time":900}}}"#.utf8)
        XCTAssertEqual(Schedule(data: old).days[2]?.windows, 3, "the week-wide count of an older save moves to its days")

        var early = Schedule.Day()   // reset Sunday 02:00: sent Saturday evening
        (early.on, early.fromStart, early.time) = (true, false, 120)
        schedule.days = [1: early]
        XCTAssertEqual(schedule.cron, ["3 21 * * 6"])

        var sunday = early, saturday = early   // Saturday sends 18:53 and 23:53, then Sunday 00:03
        (sunday.time, saturday.time) = (5 * 60, 23 * 60 + 50)
        (sunday.windows, saturday.windows) = (2, 2)
        schedule.days = [1: sunday, 7: saturday]
        XCTAssertTrue(schedule.collisions.contains { $0.weekday == 1 && $0.time == 3 })

        schedule.days = [2: work]
        let monday = Date(timeIntervalSince1970: 4 * 86400)   // 1970-01-05
        let sent = monday + 11 * 3600 + 33 * 60, reset = monday + 16.5 * 3600
        func window(_ resets: Date?, estimated: Bool = false) -> LimitWindow { LimitWindow(percent: 1, resets: resets, estimated: estimated) }
        XCTAssertNil(schedule.missed(window(reset), now: sent + 3600, calendar: calendar))
        XCTAssertNotNil(schedule.missed(window(nil), now: sent + 3600, calendar: calendar))
        XCTAssertNotNil(schedule.missed(window(reset - 3600), now: sent + 3600, calendar: calendar))
        XCTAssertNil(schedule.missed(window(nil), now: sent + 60, calendar: calendar), "too early to judge")
        XCTAssertNil(schedule.missed(window(nil, estimated: true), now: sent + 3600, calendar: calendar))
        XCTAssertTrue(schedule.request(timeZone: "UTC").contains("CRON_TZ=UTC 33 11 * * 1"))
        XCTAssertTrue(Schedule().request(timeZone: "UTC").hasPrefix("Disable"))
    }

    func testScheduleOneOffDay() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        var work = Schedule.Day()
        work.on = true
        var schedule = Schedule()
        schedule.days = [2: work, 3: work]
        let monday = Date(timeIntervalSince1970: 4 * 86400), sunday = monday - 86400 + 20 * 3600   // evening before
        var other = work
        other.time = 10 * 60
        schedule.once = .init(date: monday, day: other)
        let text = schedule.request(timeZone: "UTC", now: sunday, calendar: calendar)
        XCTAssertTrue(text.contains("CRON_TZ=UTC 33 11 * * 2") && !text.contains("* * 1"), "Monday leaves the weekly task")
        XCTAssertTrue(text.contains("CCH once 1: one time only, 1970-01-05 06:33 UTC"))
        XCTAssertEqual(schedule.days, [2: work, 3: work])
        XCTAssertEqual(schedule.occurrences(around: sunday, calendar: calendar).first { $0.sent > sunday }?.sent, monday + 6 * 3600 + 33 * 60)

        schedule.once?.day.on = false   // a day off: the next message is Tuesday's
        XCTAssertEqual(schedule.occurrences(around: sunday, calendar: calendar).first { $0.sent > sunday }?.sent,
                       monday + 86400 + 11 * 3600 + 33 * 60)

        XCTAssertFalse(schedule.needsRestore(now: monday + 86400, calendar: calendar), "never copied, nothing to restore")
        schedule.once?.day.on = true
        schedule.copied(now: sunday, calendar: calendar)
        XCTAssertFalse(schedule.needsRestore(now: monday + 3600, calendar: calendar))
        var removed = schedule
        removed.once = nil
        XCTAssertTrue(removed.needsRestore(now: sunday, calendar: calendar), "removing does not change the cloud tasks")
        removed.once = .init(date: monday + 86400, day: other)
        removed.once = nil
        XCTAssertTrue(removed.needsRestore(now: monday + 3 * 86400, calendar: calendar))
        removed.copied(now: monday, calendar: calendar)
        XCTAssertFalse(removed.needsRestore(now: monday, calendar: calendar))
        // Work at 20:00 with three windows sends until 02:33 the next night.
        var night = schedule
        night.once?.day.time = 20 * 60
        night.once?.day.windows = 3
        XCTAssertNotNil(night.upcoming(now: monday + 86400 + 3600, calendar: calendar))
        XCTAssertNil(night.upcoming(now: monday + 86400 + 3 * 3600, calendar: calendar))
        XCTAssertTrue(schedule.needsRestore(now: monday + 86400, calendar: calendar))
        XCTAssertTrue(schedule.request(timeZone: "UTC", now: monday + 86400, calendar: calendar).contains("* * 1,2"))
    }

    func testSkillSwitch() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let backups = dir.appendingPathComponent("backups")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("settings.json")
        let original = "{\n  \"enabledPlugins\": {\"a@m\": true},\n  \"skillOverrides\": {\n    \"deploy\": \"on\"\n  }\n}"
        try Data(original.utf8).write(to: file)
        func text() throws -> String { try String(contentsOf: file, encoding: .utf8) }

        let change = try XCTUnwrap(PluginSettings.setSkill("deploy", on: false, was: "on", config: dir, backups: backups))
        XCTAssertEqual(try text(), original.replacingOccurrences(of: "\"on\"", with: "\"off\""))
        XCTAssertEqual(Installed(config: dir).skillModes, ["deploy": "off"])
        // Someone else edits the file: undo still returns only that value to its old mode.
        try Data((text() + "\n").utf8).write(to: file)
        try PluginSettings.undo(change, config: dir, backups: backups)
        XCTAssertEqual(try text(), original + "\n")

        try PluginSettings.setSkill("review", on: false, was: "on", config: dir, backups: backups)
        XCTAssertEqual(Installed(config: dir).skillModes, ["deploy": "on", "review": "off"])
        XCTAssertEqual(Installed(config: dir).managed, [])
        XCTAssertThrowsError(try PluginSettings.setSkill("data:analyze", on: false, was: "on", config: dir, backups: backups))
        XCTAssertThrowsError(try PluginSettings.setSkill("x", on: false, was: "name-only", config: dir, backups: backups))
        XCTAssertThrowsError(try PluginSettings.setSkill("ship (x)", on: false, was: "on", config: dir, backups: backups))
        try Data("{}".utf8).write(to: file)
        try PluginSettings.setSkill("quote\"d", on: false, was: "on", config: dir, backups: backups)
        XCTAssertEqual(Installed(config: dir).skillModes, ["quote\"d": "off"])
    }

    func testQueuedTaskAndResume() async throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let now = Date(timeIntervalSince1970: 86400)
        let open = LimitWindow(percent: 10, resets: now + 3600, estimated: false)
        XCTAssertEqual(QueuedTask.time(after: open, now: now), now + 3780)
        XCTAssertNil(QueuedTask.time(after: LimitWindow(percent: 0, resets: nil, estimated: false), now: now))
        let text = QueuedTask.request(prompt: " run tests \n", folder: "/a b", at: now + 3780, calendar: calendar)
        XCTAssertTrue(text.contains("1970-01-02 01:03") && text.contains("in the folder /a b.") && text.hasSuffix("---\nrun tests"))

        // A stand-in for the real tool, which would open a session.
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir.appendingPathComponent(".local/bin"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let tool = dir.appendingPathComponent(".local/bin/claude")
        // Like the real one, it refuses to run outside a terminal.
        try Data("#!/bin/sh\n[ -t 0 ] && [ -t 1 ] || exit 9\nprintf '\\033[31m%s\\033[0m\\n' \"$*\" >&2\nexit 1\n".utf8).write(to: tool)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: tool.path)
        XCTAssertEqual(Resume.tool(home: dir)?.path, tool.path)
        let id = UUID().uuidString
        let failed = await Resume.open(id, folder: "/missing", tool: tool)
        XCTAssertEqual(failed, "--desktop --resume \(id)")
        let refused = await Resume.open("x; rm", folder: "", tool: tool)
        XCTAssertEqual(refused, "This session has no id that can be resumed.")
        XCTAssertTrue(Resume.alreadyOpen("Session \(id) is open in another terminal. Run /desktop there instead."))
        XCTAssertFalse(Resume.alreadyOpen("Claude Code ended with status 1."))
    }

    func testTriggerOnlyAcceptsTheRealAddress() {
        let url = "https://api.anthropic.com/v1/claude_code/routines/trig_01Ab/fire", token = "sk-ant-oat01-abcdefghij_-"
        XCTAssertNotNil(OpenWindow.Trigger(url: " \(url)\n", token: token))
        for bad in ["http://api.anthropic.com/v1/claude_code/routines/a/fire", "https://api.anthropic.com.evil.example/v1/claude_code/routines/a/fire",
                    "https://evil.example/?u=\(url)", "\(url)?x=1", "https://api.anthropic.com/v1/claude_code/routines/../fire",
                    "https://user@api.anthropic.com/v1/claude_code/routines/a/fire", "\(url)\nhttps://evil.example"] {
            XCTAssertNil(OpenWindow.Trigger(url: bad, token: token), bad)
        }
        for bad in ["", "abc", "sk-ant-short", "\(token)\" -s other", "\(token) x", "\(token)\ndelete-keychain"] {
            XCTAssertNil(OpenWindow.Trigger(url: url, token: bad), bad)
        }
    }

    /// Opt-in: writes and deletes a throwaway Keychain item.
    func testTriggerKeychain() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["CCH_KEYCHAIN"] == "1")
        let service = "CCH-test-\(UUID().uuidString)"
        defer { OpenWindow.forget(service: service) }
        let trigger = try XCTUnwrap(OpenWindow.Trigger(url: "https://api.anthropic.com/v1/claude_code/routines/a/fire",
                                                       token: "sk-ant-oat01-" + String(repeating: "x", count: 100)))
        try OpenWindow.save(trigger, service: service)
        try OpenWindow.save(trigger, service: service)
        XCTAssertEqual(OpenWindow.load(service: service), trigger)
        OpenWindow.forget(service: service)
        XCTAssertNil(OpenWindow.load(service: service))
    }
}

final class StatisticsTests: XCTestCase {
    func testScopesToolsAndFiles() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).jsonl")
        defer { try? FileManager.default.removeItem(at: url) }
        func prompt(_ id: String, _ minute: Int, _ text: String) -> String {
            #"{"type":"user","sessionId":"s","cwd":"/p","isSidechain":false,"uuid":"\#(id)","timestamp":"2026-11-02T10:\#(minute):00Z","message":{"content":"\#(text)"}}"#
        }
        func reply(_ id: String, _ minute: Int, _ model: String, _ blocks: String) -> String {
            #"{"type":"assistant","sessionId":"s","cwd":"/p","isSidechain":false,"requestId":"\#(id)","timestamp":"2026-11-02T10:\#(minute):00Z","message":{"id":"\#(id)","model":"\#(model)","content":[\#(blocks)],"usage":{"input_tokens":1000000,"iterations":[]}}}"#
        }
        func tool(_ id: String, _ name: String, _ input: String = "") -> String {
            #"{"type":"tool_use","id":"\#(id)","name":"\#(name)","input":{\#(input)}}"#
        }
        let lines = [
            prompt("u1", 10, "first"),
            reply("a", 12, "claude-opus-5-5", [tool("1", "Edit", #""file_path":"/p/x""#), tool("2", "Write", #""file_path":"/p/y""#),
                                               tool("3", "Skill", #""skill":"d:look""#), tool("4", "mcp__plugin_d_srv__q")].joined(separator: ",")),
            prompt("u2", 30, "/d:look"),
            reply("b", 50, "claude-sonnet-5-5", tool("5", "Edit", #""file_path":"/p/x""#)),
        ]
        try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: url)
        var data = FileData()
        try TranscriptParser.read(url, into: &data)
        data.toolbox.skills = ["d:look", "other"]
        var other = FileData()
        other.sessionID = "t"
        other.replies = [Reply(key: "k", date: TranscriptParser.date("2026-11-02T12:00:00Z")!, model: "claude-sonnet-5-5",
                               tokens: Tokens(input: 1_000_000), fast: false, sidechain: true)]
        // A resumed copy of the first file must not count its tool calls twice.
        var copy = data
        copy.sessionID = "z"
        let snapshot = Snapshot(files: ["a.jsonl": data, "b.jsonl": other, "c.jsonl": copy])
        let now = TranscriptParser.date("2026-11-03T00:00:00Z")!

        let all = snapshot.statistics(now: now)
        XCTAssertEqual(all.cost, snapshot.totalCost, accuracy: 1e-9)
        XCTAssertEqual(all.cost, 4 + 2 + 2, accuracy: 1e-9)
        XCTAssertEqual(all.subagentCost, 2, accuracy: 1e-9)
        XCTAssertEqual([all.sessions, all.messages, all.missingCalls], [2, 3, 1])
        XCTAssertEqual(all.worked, 120, "the 20 minute wait for the second reply is left out")
        XCTAssertEqual(all.windows.count, 1)

        let one = snapshot.statistics(session: "s", now: now)
        XCTAssertEqual(one.cost, 6, accuracy: 1e-9)
        XCTAssertEqual(one.windows[0].total, 8, accuracy: 1e-9)
        XCTAssertEqual(one.week.now, 6, accuracy: 1e-9)
        XCTAssertEqual(one.allWeek.now, 8, accuracy: 1e-9)
        XCTAssertEqual(one.opusCost, 4, accuracy: 1e-9)
        XCTAssertEqual(one.opusOnSonnet, 2, accuracy: 1e-9)
        XCTAssertEqual(one.files.map(\.path), ["/p/x", "/p/y"])
        XCTAssertEqual(one.files.map(\.cost), [2 + 2, 2])
        XCTAssertEqual(one.files.map(\.edits), [2, 1])
        let usage = Dictionary(uniqueKeysWithValues: one.usage.map { ($0.title, $0) })
        XCTAssertEqual(usage["Skills"]?.used.map(\.count), [2], "one Skill call and one typed command")
        XCTAssertEqual(usage["Skills"]?.unused, ["other"])
        XCTAssertEqual(usage["Plugins"]?.used.map(\.count), [3])
        XCTAssertEqual(usage["Connectors"]?.used.map(\.name), ["plugin_d_srv"])
        XCTAssertEqual(usage["Tools"]?.used.first?.count, 2)

        let folder = snapshot.sessions.first { $0.id == "s" }!.project
        let project = snapshot.statistics(project: folder, now: now)
        XCTAssertEqual(project.cost, snapshot.sessions.filter { $0.project == folder }.reduce(0) { $0 + $1.cost }, accuracy: 1e-9)
        XCTAssertEqual(project.projects, 1)
        XCTAssertEqual(snapshot.statistics(project: "/nowhere", now: now).cost, 0)
        let late = TranscriptParser.date("2026-11-02T11:30:00Z")!
        let recent = snapshot.statistics(since: late, now: now)
        XCTAssertEqual(recent.cost, snapshot.timeline.filter { $0.date >= late }.reduce(0) { $0 + $1.cost }, accuracy: 1e-9)
        XCTAssertLessThan(recent.cost, all.cost)
        XCTAssertEqual(snapshot.statistics(since: now + 1, now: now).cost, 0)
    }
}
