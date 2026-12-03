import Foundation

public enum Format {
    public static func money(_ value: Double) -> String {
        value > 0 && value < 0.01 ? "<$0.01" : "$" + value.formatted(.number.precision(.fractionLength(2)).locale(locale))
    }
    /// $950, $1.2k, $12.3k, $1.2M: for tight places and chart axes. Whole numbers lose their ".0".
    public static func compactMoney(_ value: Double) -> String {
        let (scaled, suffix) = value >= 1e6 ? (value / 1e6, "M") : value >= 1000 ? (value / 1000, "k") : (value, "")
        if suffix.isEmpty { return value == value.rounded() ? String(format: "$%.0f", value) : money(value) }
        let text = String(format: "%.1f", scaled)
        return "$" + (text.hasSuffix(".0") ? String(text.dropLast(2)) : text) + suffix
    }
    public static func tokens(_ value: Int) -> String {
        value >= 1_000_000 ? String(format: "%.1fM", Double(value) / 1e6) : value >= 1000 ? "\(value / 1000)k" : "\(value)"
    }
    public static func duration(_ seconds: TimeInterval) -> String {
        let minutes = max(0, Int(seconds) / 60)
        if minutes >= 1440 { return "\(minutes / 1440)d \(minutes % 1440 / 60)h" }
        return minutes >= 60 ? "\(minutes / 60)h \(String(format: "%02d", minutes % 60))m" : "\(minutes)m"
    }
    /// Working time in hours however long ("14h 20m"), unlike `duration`, which switches to days.
    public static func hours(_ seconds: TimeInterval) -> String {
        let minutes = max(0, Int(seconds) / 60)
        return minutes >= 60 ? "\(minutes / 60)h \(String(format: "%02d", minutes % 60))m" : "\(minutes)m"
    }
    public static let locale = Locale(identifier: "en_GB")
    public static func date(_ date: Date) -> String {
        date.formatted(.dateTime.day().month(.abbreviated).hour().minute().locale(locale))
    }
    /// The largest unit only, for a tight menu bar.
    public static func shortDuration(_ seconds: TimeInterval) -> String {
        let minutes = max(0, Int(seconds) / 60)
        return minutes >= 1440 ? "\(minutes / 1440)d" : minutes >= 60 ? "\(minutes / 60)h" : "\(minutes)m"
    }
    public static func shortMoney(_ value: Double) -> String { value >= 1000 ? compactMoney(value) : value >= 1 ? String(format: "$%.0f", value) : money(value) }
    public static func clock(_ date: Date) -> String { date.formatted(.dateTime.hour().minute().locale(locale)) }
}
