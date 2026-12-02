import Foundation

/// "Open a window now": calls the API trigger of a cloud task the user made, with that task's own token.
/// The token comes from the user, is kept in this app's own Keychain item and is sent only to the trigger address.
public enum OpenWindow {
    public struct Trigger: Equatable, Sendable {
        let url: String
        let token: String

        /// nil unless both look exactly like what claude.ai shows; the token must never go anywhere else.
        public init?(url: String, token: String) {
            let url = url.trimmingCharacters(in: .whitespacesAndNewlines), token = token.trimmingCharacters(in: .whitespacesAndNewlines)
            // Whole-string matches with no spaces or quotes, so both are also safe on a `security` command line.
            func whole(_ text: String, _ pattern: String) -> Bool {
                text.range(of: pattern, options: .regularExpression) == text.startIndex..<text.endIndex
            }
            guard whole(url, "https://api\\.anthropic\\.com/v1/claude_code/routines/[A-Za-z0-9_-]+/fire"),
                  whole(token, "sk-ant-[A-Za-z0-9_-]{10,1000}") else { return nil }
            (self.url, self.token) = (url, token)
        }

        var request: URLRequest {
            var request = URLRequest(url: URL(string: url)!, timeoutInterval: 30)
            request.httpMethod = "POST"
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            request.setValue("experimental-cc-routine-2026-04-01", forHTTPHeaderField: "anthropic-beta")
            request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = Data("{}".utf8)
            return request
        }
    }

    static let service = "io.github.claude-code-helper.trigger"

    public static func save(_ trigger: Trigger, service: String? = nil) throws {
        // On standard input, so the token never shows in the process list.
        try security(["-i"], input: "add-generic-password -U -a trigger -s \(service ?? Self.service) -w \"\(trigger.url) \(trigger.token)\"\n")
        guard load(service: service) == trigger else { throw Failure.notSaved }
    }

    public static func load(service: String? = nil) -> Trigger? {
        guard let value = try? security(["find-generic-password", "-s", service ?? Self.service, "-w"]) else { return nil }
        let parts = value.split(whereSeparator: \.isWhitespace).map(String.init)
        return parts.count == 2 ? Trigger(url: parts[0], token: parts[1]) : nil
    }

    public static func forget(service: String? = nil) {
        _ = try? security(["delete-generic-password", "-s", service ?? Self.service])
    }

    /// nil when the task was started; otherwise why not.
    public static func fire(_ trigger: Trigger) async -> String? {
        do {
            let (_, status) = try await send(trigger.request)
            switch status {
            case 200..<300: return nil
            case 401, 403: return "The token was refused. Generate a new one for the task and save it again."
            case 429: return "Too many runs for now. Try again later."
            default: return "Anthropic answered with HTTP \(status). The task may have started; check claude.ai before trying again."
            }
        } catch { return "\(error.localizedDescription) The task may have started; check claude.ai before trying again." }
    }

    enum Failure: Error { case keychain, notSaved }

    // MARK: Keychain, through the `security` tool so macOS does not prompt

    @discardableResult
    static func security(_ arguments: [String], input: String? = nil) throws -> String {
        let process = Process(), output = Pipe(), stdin = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/security")
        process.arguments = arguments
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        process.standardInput = stdin
        try process.run()
        if let input { try stdin.fileHandleForWriting.write(contentsOf: Data(input.utf8)) }
        try stdin.fileHandleForWriting.close()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw Failure.keychain }
        return String(decoding: data, as: UTF8.self)
    }

    // MARK: Network

    /// A redirect must not carry a token to another address.
    private final class NoRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest) async -> URLRequest? { nil }
    }

    static func send(_ request: URLRequest) async throws -> (Data, Int) {
        var request = request
        request.setValue("ClaudeCodeHelper", forHTTPHeaderField: "User-Agent")
        let session = URLSession(configuration: .ephemeral, delegate: NoRedirects(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(for: request)
        return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
    }
}
