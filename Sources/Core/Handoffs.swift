import Foundation

/// Things the app hands over to Claude Code instead of doing them itself.
public enum QueuedTask {
    /// Text to paste into Claude. The app runs nothing; permissions stay with the Claude app.
    public static func request(prompt: String, folder: String, at: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: at)
        let stamp = String(format: "%04d-%02d-%02d %02d:%02d", c.year!, c.month!, c.day!, c.hour!, c.minute!)
        return """
        Create a one-time scheduled task in the Claude desktop app (local, not a cloud routine) that runs once at \(stamp) \(calendar.timeZone.identifier)\(folder.isEmpty ? "" : " in the folder \(folder)").
        Keep the normal permission prompts; do not bypass them. Show me the task and its time before saving it.
        The task's prompt is everything below this line.
        ---
        \(prompt.trimmingCharacters(in: .whitespacesAndNewlines))
        """
    }

    /// A few minutes after the open window ends, so the task starts in a new one.
    public static func time(after window: LimitWindow, now: Date) -> Date? {
        window.resets.flatMap { $0 > now ? $0 + 180 : nil }
    }
}

public enum Resume {
    /// Where Claude Code's command line tool usually lives.
    public static func tool(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL? {
        [home.appendingPathComponent(".local/bin/claude").path, "/opt/homebrew/bin/claude", "/usr/local/bin/claude"]
            .first { FileManager.default.isExecutableFile(atPath: $0) }.map { URL(fileURLWithPath: $0) }
    }

    /// The tool's refusal for a session that a running Claude Code already holds (the desktop app or a terminal).
    /// shortcut: matches the tool's wording; if it changes, its own message is shown instead.
    public static func alreadyOpen(_ message: String) -> Bool { message.contains("is open in another") }

    /// Asks the tool to open the session in the Claude desktop app; the returned text says why it did not.
    public static func open(_ session: String, folder: String, tool: URL) async -> String? {
        // The id comes from a log file and becomes an argument.
        guard UUID(uuidString: session) != nil else { return "This session has no id that can be resumed." }
        // A file, not a pipe: a helper process the tool leaves behind would keep a pipe open for ever.
        let log = FileManager.default.temporaryDirectory.appendingPathComponent("cch-resume-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: log) }
        guard FileManager.default.createFile(atPath: log.path, contents: nil, attributes: [.posixPermissions: 0o600])
        else { return "A temporary file could not be created." }
        let process = Process()
        // The tool refuses `--desktop` unless it runs in a terminal; `script` gives it one and logs what it prints.
        process.executableURL = URL(fileURLWithPath: "/usr/bin/script")
        process.arguments = ["-q", log.path, tool.path, "--desktop", "--resume", session]
        // Touching a project in these folders would raise a permission prompt in this app's name.
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let guarded = ["Desktop", "Documents", "Downloads"].contains { (folder + "/").hasPrefix("\(home)/\($0)/") }
        var directory: ObjCBool = false
        if !guarded, FileManager.default.fileExists(atPath: folder, isDirectory: &directory), directory.boolValue {
            process.currentDirectoryURL = URL(fileURLWithPath: folder)
        }
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do { try await process.finish(within: 30) } catch { return error.localizedDescription }
        guard process.terminationStatus != 0 else { return nil }
        // Drop the terminal's colour codes, its echo of the end of input and other control characters.
        let message = String(decoding: (try? Data(contentsOf: log)) ?? Data(), as: UTF8.self)
            .replacingOccurrences(of: "\u{1B}\\[[0-?]*[ -/]*[@-~]|\\^D\u{8}\u{8}|[\\x00-\\x09\\x0B-\\x1F]", with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return message.isEmpty ? "Claude Code ended with status \(process.terminationStatus)." : String(message.prefix(300))
    }
}

extension Process {
    /// Runs to the end. A tool that waits for input or a sign-in must not run on unseen.
    func finish(within seconds: Int) async throws {
        let ended = AsyncStream<Void> { stream in terminationHandler = { _ in stream.finish() } }
        try run()
        let limit = Task {
            try await Task.sleep(for: .seconds(seconds))
            terminate()
            try await Task.sleep(for: .seconds(5))
            kill(processIdentifier, SIGKILL)
        }
        defer { limit.cancel() }
        for await _ in ended {}
    }
}
