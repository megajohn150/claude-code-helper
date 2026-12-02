import Foundation

/// Opt-in live limits: asks Claude Code's own command line tool for `/usage`. The app reads no login.
/// shortcut: `/usage` outside a terminal is undocumented and its answer is plain text; if the wording changes
/// the app shows an error and goes back to estimates.
public enum LiveLimits {
    public enum Failure: Error, Equatable {
        case noTool, noFigures, spent
        case tool(String)

        public var message: String {
            switch self {
            case .noTool: "Claude Code's command line tool was not found."
            case .noFigures: "Claude Code gave no limit figures. Its tool may not be signed in (\"claude auth login\"), or its answer has changed."
            case .spent: "Claude Code sent the question to a model, which uses your limit, so live limits were switched off."
            case .tool(let why): why
            }
        }
    }

    public struct Reading: Sendable {
        public var fiveHour: (percent: Double, resets: Date?)?
        public var week: (percent: Double, resets: Date?)?
    }

    /// Local command only: no customisations, tools or saved session, and a small budget should it ever reach a model.
    static let arguments = ["-p", "/usage", "--output-format", "json", "--no-session-persistence", "--safe-mode",
                            "--strict-mcp-config", "--tools", "", "--model", "haiku", "--max-budget-usd", "0.01"]

    /// `folder` is where the tool runs; it should be empty and the app's own.
    public static func fetch(tool: URL, folder: URL, now: Date = Date()) async throws -> Reading {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let output = FileManager.default.temporaryDirectory.appendingPathComponent("cch-usage-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: output) }
        guard FileManager.default.createFile(atPath: output.path, contents: nil, attributes: [.posixPermissions: 0o600]),
              let handle = try? FileHandle(forWritingTo: output) else { throw Failure.tool("A temporary file could not be created.") }
        defer { try? handle.close() }
        let process = Process()
        process.executableURL = tool
        process.arguments = arguments
        process.currentDirectoryURL = folder
        // An update started by an unseen run could be cut off by the time limit.
        process.environment = ProcessInfo.processInfo.environment.merging(["DISABLE_AUTOUPDATER": "1"]) { $1 }
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = handle
        process.standardError = FileHandle.nullDevice
        do { try await process.finish(within: 30) } catch { throw Failure.tool(error.localizedDescription) }
        return try parse((try? Data(contentsOf: output)) ?? Data(), now: now)
    }

    static func parse(_ data: Data, now: Date) throws -> Reading {
        let json = try? JSONSerialization.jsonObject(with: data)
        guard let answer = (json as? [String: Any]) ?? (json as? [[String: Any]])?.last else { throw Failure.noFigures }
        // A local command takes no turns; anything else used the limit.
        guard answer["num_turns"] as? Int == 0 else { throw Failure.spent }
        let lines = (answer["result"] as? String ?? "").split(separator: "\n").map(String.init)
        func window(_ name: String) -> (Double, Date?)? {
            guard let line = lines.first(where: { $0.hasPrefix("\(name): ") }),
                  let match = line.firstMatch(of: #/: ([0-9.]+)% used(.*)$/#), let percent = Double(match.1) else { return nil }
            guard match.2.contains("resets") else { return percent == 0 ? (percent, nil) : nil }
            guard let reset = match.2.firstMatch(of: #/resets (.+) \(([^)]+)\)/#),
                  let date = date(String(reset.1), zone: String(reset.2), now: now) else { return nil }
            return (percent, date)
        }
        let reading = Reading(fiveHour: window("Current session"), week: window("Current week (all models)"))
        guard reading.fiveHour != nil || reading.week != nil else { throw Failure.noFigures }
        return reading
    }

    /// "Dec 6 at 3pm", "Nov 30 at 11:10am" or just "3pm": the next such moment.
    static func date(_ text: String, zone: String, now: Date) -> Date? {
        guard let zone = TimeZone(identifier: zone) else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = zone
        let today = calendar.dateComponents([.year, .month, .day], from: now)
        let year = today.year!
        let dated = [year, year + 1].map { "\($0) \(text)" }
        let timed = [0, 1].map { shift -> String in
            let day = calendar.dateComponents([.year, .month, .day], from: calendar.date(byAdding: .day, value: shift, to: now)!)
            return "\(day.year!)-\(day.month!)-\(day.day!) \(text)"
        }
        for (formats, candidates) in [(["yyyy MMM d 'at' h:mma", "yyyy MMM d 'at' ha"], dated), (["yyyy-M-d h:mma", "yyyy-M-d ha"], timed)] {
            for candidate in candidates {
                for format in formats {
                    formatter.dateFormat = format
                    // A reset is never far in the past; a minute of slack covers a window that is just ending.
                    if let date = formatter.date(from: candidate), date > now - 60, date < now + 8 * 86400 { return date }
                }
            }
        }
        return nil
    }
}
