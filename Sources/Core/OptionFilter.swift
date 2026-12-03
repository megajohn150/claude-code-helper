import Foundation

public enum OptionFilter {
    /// The options whose title contains every word of `query`, ignoring case and accents (also Polish ł); all of them for an empty query.
    public static func matching(_ options: [(String, String)], query: String) -> [(String, String)] {
        let words = query.split(whereSeparator: \.isWhitespace).map { plain(String($0)) }
        guard !words.isEmpty else { return options }
        return options.filter { option in
            let title = plain(option.1)
            return words.allSatisfy { title.contains($0) }
        }
    }

    // ł has no accent to strip, so it is mapped by hand.
    private static func plain(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).replacingOccurrences(of: "ł", with: "l")
    }
}
