import Foundation

public struct Tokens: Codable, Equatable, Sendable {
    public var input = 0, output = 0, cacheRead = 0, write5m = 0, write1h = 0, webSearches = 0
    public init(input: Int = 0, output: Int = 0, cacheRead: Int = 0, write5m: Int = 0, write1h: Int = 0, webSearches: Int = 0) {
        (self.input, self.output, self.cacheRead) = (input, output, cacheRead)
        (self.write5m, self.write1h, self.webSearches) = (write5m, write1h, webSearches)
    }
    /// Size of the prompt that was sent, i.e. how big the conversation had grown.
    public var context: Int { input + cacheRead + write5m + write1h }
    public var total: Int { context + output }
}

public enum Pricing {
    /// API list prices in USD per million tokens, as of 2026-11.
    /// shortcut: hardcoded table, update here when a model ships; unknown models show as "unpriced".
    private static let table: [(prefix: String, input: Double, output: Double, cacheRead: Double, fast: Double)] = [
        ("claude-fable-5-2", 8, 40, 0.20, 2), ("claude-mythos-5-2", 8, 40, 0.20, 2),
        ("claude-fable-5-1", 10, 50, 0.25, 1), ("claude-mythos-5-1", 10, 50, 0.25, 1),
        ("claude-fable-5", 10, 50, 1.00, 1),
        ("claude-opus-5-5", 4, 20, 0.20, 2),
        ("claude-opus-5", 5, 25, 0.50, 2), ("claude-opus-4-8", 5, 25, 0.50, 2),
        ("claude-opus-4-7", 5, 25, 0.50, 1), ("claude-opus-4-6", 5, 25, 0.50, 1), ("claude-opus-4-5", 5, 25, 0.50, 1),
        ("claude-sonnet-5-5", 2, 10, 0.10, 1), ("claude-sonnet-5", 2, 10, 0.20, 1),
        ("claude-sonnet-4-6", 3, 15, 0.30, 1), ("claude-sonnet-4-5", 3, 15, 0.30, 1),
        ("claude-haiku-5-5", 0.10, 0.50, 0.01, 1), ("claude-haiku-4-5", 1, 5, 0.10, 1),
    ]

    /// Exact id, or id followed by a date / context suffix. `claude-opus-5-9` must not match `claude-opus-5`.
    private static func matches(_ model: String, _ prefix: String) -> Bool {
        guard model.hasPrefix(prefix) else { return false }
        let rest = model.dropFirst(prefix.count)
        return rest.isEmpty || rest.hasPrefix("[") || (rest.hasPrefix("-") && rest.dropFirst().prefix(8).count == 8 && rest.dropFirst().prefix(8).allSatisfy(\.isNumber))
    }

    /// USD, or nil when the model has no known price.
    public static func cost(model: String, tokens t: Tokens, fast: Bool = false) -> Double? {
        guard let p = table.first(where: { matches(model, $0.prefix) }) else { return nil }
        var (input, output, read) = (p.input, p.output, p.cacheRead)
        if p.prefix == "claude-haiku-5-5" && t.context > 100_000 { (input, output, read) = (0.50, 2.50, 0.05) }
        let tokenCost = (Double(t.input) * input + Double(t.output) * output + Double(t.cacheRead) * read
            + Double(t.write5m) * input * 1.25 + Double(t.write1h) * input * 2) / 1_000_000
        return tokenCost * (fast ? p.fast : 1) + Double(t.webSearches) * 0.01
    }

    /// "claude-opus-5-5" -> "opus"; anything that is not Opus, Sonnet or Haiku -> "other".
    public static func family(_ model: String) -> String {
        ["opus", "sonnet", "haiku"].first { model.contains($0) } ?? "other"
    }

    /// "claude-opus-5-5" -> "Opus 5.5"
    public static func displayName(_ model: String) -> String {
        var parts = model.split(separator: "-").map(String.init)
        if parts.first == "claude" { parts.removeFirst() }
        guard let family = parts.first else { return model }
        let version = parts.dropFirst().filter { $0.count < 8 }.joined(separator: ".")
        return version.isEmpty ? family.capitalized : "\(family.capitalized) \(version)"
    }
}
